package com.abuzar.wristlink.ui.screens

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.abuzar.wristlink.health.Capabilities
import com.abuzar.wristlink.ui.components.Footnote
import com.abuzar.wristlink.ui.components.ScreenTitle
import com.abuzar.wristlink.ui.components.SectionLabel
import com.abuzar.wristlink.ui.components.Spinner
import com.abuzar.wristlink.ui.components.WatchList

/** What this watch says an app can measure on it. Opening it asks again, and writes the long lists to the log. */
@Composable
fun CapabilitiesScreen() {
    val context = LocalContext.current.applicationContext
    val groups by produceState<List<Capabilities.Group>?>(null) { value = Capabilities.read(context) }
    CapabilitiesContent(groups)
}

@Composable
fun CapabilitiesContent(groups: List<Capabilities.Group>?) {
    WatchList {
        item { ScreenTitle("This watch") }
        if (groups == null) {
            item { Box(Modifier.fillMaxWidth().padding(top = 18.dp), contentAlignment = Alignment.Center) { Spinner() } }
        } else {
            for (group in groups) {
                item { SectionLabel(group.title) }
                for (line in group.lines) item { Footnote(line) }
            }
            item { Footnote("What the watch says an app like WristLink can measure here. Looking switches nothing on.") }
        }
    }
}
