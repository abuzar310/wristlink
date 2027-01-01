package com.abuzar.wristlink.tile

import android.content.Context
import androidx.concurrent.futures.CallbackToFutureAdapter
import androidx.wear.protolayout.ActionBuilders
import androidx.wear.protolayout.ColorBuilders.argb
import androidx.wear.protolayout.DimensionBuilders.dp
import androidx.wear.protolayout.LayoutElementBuilders
import androidx.wear.protolayout.ModifiersBuilders
import androidx.wear.protolayout.ResourceBuilders
import androidx.wear.protolayout.TimelineBuilders
import androidx.wear.protolayout.material.Text
import androidx.wear.protolayout.material.Typography
import androidx.wear.protolayout.material.layouts.PrimaryLayout
import androidx.wear.tiles.RequestBuilders
import androidx.wear.tiles.TileBuilders
import androidx.wear.tiles.TileService
import com.abuzar.wristlink.ui.WorkoutActivity
import com.abuzar.wristlink.workout.Effort
import com.abuzar.wristlink.workout.WorkoutStore
import com.google.common.util.concurrent.ListenableFuture

/**
 * Today at a glance, one swipe from the watch face: steps, calories, the effort of the day's
 * workouts, and the recovery the iPhone app worked out. A tap opens Workout.
 */
class TodayTileService : TileService() {

    companion object {
        private const val RESOURCES_VERSION = "1"

        private const val COLOR_TITLE = 0xFF30D158.toInt()
        private const val COLOR_TEXT = 0xFFFFFFFF.toInt()
        private const val COLOR_DETAIL = 0xFFA1A1A6.toInt()
        private const val COLOR_GOOD = 0xFF30D158.toInt()
        private const val COLOR_MIDDLE = 0xFFFF9F0A.toInt()
        private const val COLOR_LOW = 0xFFFF453A.toInt()

        fun requestUpdate(context: Context) {
            runCatching { getUpdater(context).requestUpdate(TodayTileService::class.java) }
        }
    }

    override fun onTileRequest(requestParams: RequestBuilders.TileRequest): ListenableFuture<TileBuilders.Tile> {
        val store = WorkoutStore(this)
        val steps = store.stepsToday()
        val calories = store.caloriesToday()
        val recovery = store.recoveryToday()
        val effort = Effort.score(store.loadToday())

        val content = LayoutElementBuilders.Column.Builder()
            .setModifiers(ModifiersBuilders.Modifiers.Builder().setClickable(openWorkout()).build())
            .addContent(text(steps?.let { "%,d".format(it) } ?: "--", Typography.TYPOGRAPHY_DISPLAY3, COLOR_TEXT))
            .addContent(text("steps", Typography.TYPOGRAPHY_CAPTION2, COLOR_DETAIL))
            .addContent(LayoutElementBuilders.Spacer.Builder().setHeight(dp(5f)).build())
            .addContent(
                text("${calories?.let { "%,d".format(it) } ?: "--"} kcal · effort %.1f".format(effort), Typography.TYPOGRAPHY_CAPTION1, COLOR_TEXT)
            )
            .addContent(
                if (recovery == null) text("Recovery comes from the iPhone", Typography.TYPOGRAPHY_CAPTION2, COLOR_DETAIL)
                else text(
                    "Recovery $recovery%",
                    Typography.TYPOGRAPHY_CAPTION1,
                    if (recovery >= 67) COLOR_GOOD else if (recovery >= 34) COLOR_MIDDLE else COLOR_LOW
                )
            )
            .build()

        val layout = PrimaryLayout.Builder(requestParams.deviceConfiguration)
            .setResponsiveContentInsetEnabled(true)
            .setPrimaryLabelTextContent(text("Today", Typography.TYPOGRAPHY_CAPTION1, COLOR_TITLE))
            .setContent(content)
            .build()

        val tile = TileBuilders.Tile.Builder()
            .setResourcesVersion(RESOURCES_VERSION)
            .setTileTimeline(TimelineBuilders.Timeline.fromLayoutElement(layout))
            // The numbers change through the day; new ones also ask for a fresh tile themselves
            .setFreshnessIntervalMillis(15 * 60_000L)
            .build()
        return immediateFuture(tile)
    }

    override fun onTileResourcesRequest(
        requestParams: RequestBuilders.ResourcesRequest
    ): ListenableFuture<ResourceBuilders.Resources> =
        immediateFuture(ResourceBuilders.Resources.Builder().setVersion(RESOURCES_VERSION).build())

    private fun text(value: String, typography: Int, color: Int): Text =
        Text.Builder(this, value)
            .setTypography(typography)
            .setColor(argb(color))
            .setMaxLines(1)
            .build()

    private fun openWorkout(): ModifiersBuilders.Clickable =
        ModifiersBuilders.Clickable.Builder()
            .setId("open")
            .setOnClick(
                ActionBuilders.LaunchAction.Builder()
                    .setAndroidActivity(
                        ActionBuilders.AndroidActivity.Builder()
                            .setPackageName(packageName)
                            .setClassName(WorkoutActivity::class.java.name)
                            .build()
                    )
                    .build()
            )
            .build()

    private fun <T> immediateFuture(value: T): ListenableFuture<T> =
        CallbackToFutureAdapter.getFuture { completer ->
            completer.set(value)
            "immediateFuture"
        }
}
