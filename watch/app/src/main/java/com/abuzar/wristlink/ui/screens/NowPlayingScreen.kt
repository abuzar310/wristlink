package com.abuzar.wristlink.ui.screens

import android.os.SystemClock
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.rotary.onRotaryScrollEvent
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Scaffold
import androidx.wear.compose.material.Text
import androidx.wear.compose.material.TimeText
import com.abuzar.wristlink.R
import com.abuzar.wristlink.ams.AmsConstants
import com.abuzar.wristlink.ams.AmsMediaManager
import com.abuzar.wristlink.ui.components.IconBadge
import com.abuzar.wristlink.ui.components.ProgressRing
import com.abuzar.wristlink.ui.components.RoundIconButton
import com.abuzar.wristlink.ui.theme.Sys
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow

/** Rotary scroll needed for one volume step; a bezel click or a short crown turn. */
private const val ROTARY_VOLUME_STEP_PX = 50f

/**
 * Remote control for whatever is playing on the iPhone (via Apple Media Service).
 * The rotating bezel / crown changes the volume.
 */
@Composable
fun NowPlayingScreen(media: AmsMediaManager?) {
    val fallback = remember { MutableStateFlow(AmsMediaManager.MediaState()) }
    val state by (media?.state ?: fallback).collectAsState()

    // iOS only reports the position on changes, so tick it locally while playing
    var now by remember { mutableLongStateOf(SystemClock.elapsedRealtime()) }
    LaunchedEffect(state.isPlaying, state.elapsedReportedAt) {
        now = SystemClock.elapsedRealtime()
        while (state.isPlaying) {
            delay(1000)
            now = SystemClock.elapsedRealtime()
        }
    }

    // iOS only sends changes; ask for the current track whenever the player is opened
    LaunchedEffect(media) { media?.refresh() }

    val focusRequester = remember { FocusRequester() }
    var rotaryScroll by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(Unit) { focusRequester.requestFocus() }

    Scaffold(
        timeText = { TimeText() },
        modifier = Modifier
            .fillMaxSize()
            .onRotaryScrollEvent { event ->
                rotaryScroll += event.verticalScrollPixels
                if (rotaryScroll >= ROTARY_VOLUME_STEP_PX) {
                    media?.volumeUp()
                    rotaryScroll = 0f
                } else if (rotaryScroll <= -ROTARY_VOLUME_STEP_PX) {
                    media?.volumeDown()
                    rotaryScroll = 0f
                }
                true
            }
            .focusRequester(focusRequester)
            .focusable()
    ) {
        NowPlayingContent(
            state = state,
            progress = if (state.durationSeconds > 0f) state.elapsedAt(now) / state.durationSeconds else 0f,
            onPrevious = { media?.previousTrack() },
            onPlayPause = { media?.togglePlayPause() },
            onNext = { media?.nextTrack() },
            onQuieter = { media?.volumeDown() },
            onLouder = { media?.volumeUp() }
        )
    }
}

@Composable
fun NowPlayingContent(
    state: AmsMediaManager.MediaState,
    progress: Float,
    onPrevious: () -> Unit = {},
    onPlayPause: () -> Unit = {},
    onNext: () -> Unit = {},
    onQuieter: () -> Unit = {},
    onLouder: () -> Unit = {}
) {
    // Until iOS tells us which commands the player supports, allow everything
    fun supported(command: Byte) = state.supportedCommands.isEmpty() || state.supports(command)

    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        if (!state.available || !state.hasPlayer) {
            Column(Modifier.padding(horizontal = 26.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                IconBadge(R.drawable.ic_music_note, Sys.Pink, 48.dp)
                Spacer(Modifier.height(8.dp))
                Text(
                    if (state.available) "Not Playing" else "iPhone not connected",
                    style = MaterialTheme.typography.title3,
                    textAlign = TextAlign.Center
                )
                Text(
                    if (state.available) "Start something on your iPhone" else "Open WristLink to connect it",
                    style = MaterialTheme.typography.caption1,
                    color = Sys.Secondary,
                    textAlign = TextAlign.Center
                )
            }
            return@Box
        }

        state.volume?.let { VolumeArc(it) }

        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            modifier = Modifier.padding(top = 20.dp)
        ) {
            // Before a track is loaded the player's name is all there is: show it as the title
            Text(
                text = state.title.ifEmpty { state.playerName },
                style = MaterialTheme.typography.title3,
                textAlign = TextAlign.Center,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(horizontal = 32.dp)
            )
            Text(
                text = state.artist.ifEmpty { if (state.title.isEmpty()) "" else state.playerName },
                style = MaterialTheme.typography.caption1,
                color = Sys.Secondary,
                textAlign = TextAlign.Center,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(horizontal = 28.dp)
            )
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.padding(top = 9.dp, bottom = 5.dp)
            ) {
                RoundIconButton(
                    R.drawable.ic_skip_previous, "Previous", onPrevious, 50.dp, Color.Transparent,
                    enabled = supported(AmsConstants.COMMAND_PREVIOUS_TRACK)
                )
                Box(contentAlignment = Alignment.Center) {
                    RoundIconButton(
                        if (state.isPlaying) R.drawable.ic_pause else R.drawable.ic_play,
                        if (state.isPlaying) "Pause" else "Play",
                        onPlayPause, 62.dp
                    )
                    ProgressRing(progress, Color.White, 4.dp, Modifier.size(74.dp))
                }
                RoundIconButton(
                    R.drawable.ic_skip_next, "Next", onNext, 50.dp, Color.Transparent,
                    enabled = supported(AmsConstants.COMMAND_NEXT_TRACK)
                )
            }
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                RoundIconButton(
                    R.drawable.ic_volume_down, "Volume down", onQuieter, 38.dp,
                    enabled = supported(AmsConstants.COMMAND_VOLUME_DOWN)
                )
                RoundIconButton(
                    R.drawable.ic_volume_up, "Volume up", onLouder, 38.dp,
                    enabled = supported(AmsConstants.COMMAND_VOLUME_UP)
                )
            }
        }
    }
}

/** The volume beside the crown, brightest just after it changed. */
@Composable
private fun VolumeArc(volume: Float) {
    var fresh by remember { mutableStateOf(false) }
    LaunchedEffect(volume) {
        fresh = true
        delay(1500)
        fresh = false
    }
    val strength by animateFloatAsState(if (fresh) 1f else 0.55f, label = "volume")
    val level by animateFloatAsState(volume.coerceIn(0f, 1f), label = "level")
    Canvas(Modifier.fillMaxSize().padding(5.dp).graphicsLayer { alpha = strength }) {
        val stroke = Stroke(5.dp.toPx(), cap = StrokeCap.Round)
        val corner = Offset(stroke.width / 2, stroke.width / 2)
        val box = Size(size.width - stroke.width, size.height - stroke.width)
        drawArc(Sys.PlatterHigh, -24f, 48f, false, corner, box, style = stroke)
        if (level > 0f) drawArc(Sys.Green, 24f - 48f * level, 48f * level, false, corner, box, style = stroke)
    }
}
