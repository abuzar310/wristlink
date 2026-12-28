package com.abuzar.wristlink.ui.screens

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.wear.compose.material.Icon
import com.abuzar.wristlink.R
import com.abuzar.wristlink.ui.components.CapsuleButton
import com.abuzar.wristlink.ui.components.Footnote
import com.abuzar.wristlink.ui.components.ListRow
import com.abuzar.wristlink.ui.components.ScreenTitle
import com.abuzar.wristlink.ui.components.WatchList
import com.abuzar.wristlink.ui.theme.Sys

@Composable
fun OnboardingScreen(onComplete: () -> Unit) {
    WatchList(showTime = false) {
        item {
            Box(Modifier.fillMaxWidth().padding(bottom = 2.dp), contentAlignment = Alignment.Center) {
                Icon(
                    painterResource(R.drawable.ic_launcher),
                    contentDescription = null,
                    tint = Color.Unspecified,
                    modifier = Modifier.size(56.dp)
                )
            }
        }
        item { ScreenTitle("WristLink") }
        item { Footnote("Your iPhone, on your Galaxy Watch.", centered = true) }
        item { CapsuleButton("Get Started", onComplete) }
        item {
            ListRow(
                "Notifications and calls", "They show here as they reach your iPhone",
                icon = R.drawable.ic_notif_other, tint = Sys.Red
            )
        }
        item { ListRow("Music", "Play, skip and change the volume", icon = R.drawable.ic_music_note, tint = Sys.Pink) }
        item { ListRow("Health", "Your readings, in the iPhone app", icon = R.drawable.ic_notif_health, tint = Sys.Green) }
        item { Footnote("Keep Bluetooth on, on both.", centered = true) }
    }
}
