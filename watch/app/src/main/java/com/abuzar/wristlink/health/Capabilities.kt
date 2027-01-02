package com.abuzar.wristlink.health

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.content.pm.PermissionInfo
import android.hardware.Sensor
import android.hardware.SensorManager
import android.os.Build
import android.util.Log
import androidx.health.services.client.HealthServices
import androidx.health.services.client.data.DataType
import androidx.health.services.client.data.ExerciseType
import androidx.health.services.client.data.HealthEvent
import androidx.health.services.client.data.UserActivityState
import com.abuzar.wristlink.BuildConfig
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.guava.await

/**
 * What this watch says an app like this one can measure on it: Wear OS's own lists, the sensors
 * there are, and which of Samsung's parts are installed. Only asked, never measured, so looking
 * switches nothing on. It is for deciding what can be built for this watch, and is also written to
 * the log under [TAG].
 */
object Capabilities {
    const val TAG = "WristLinkCan"

    /** [lines] are for the screen; [more] is too long for it and goes to the log only. */
    data class Group(val title: String, val lines: List<String>, val more: List<String> = emptyList())

    suspend fun read(context: Context): List<Group> {
        val groups = listOf(
            group("Watch") { watch() },
            group("Through the day") { passive(context) },
            group("On demand") { measure(context) },
            group("In a workout") { workouts(context) },
            group("Sensors") { sensors(context) },
            group("Installed") { installed(context) },
            group("Allowed") { allowed(context) }
        )
        groups.forEach { g -> (g.lines + g.more).forEach { Log.i(TAG, "${g.title}: $it") } }
        return groups
    }

    /** One list that can't be had doesn't take the others with it. */
    private suspend fun group(title: String, lines: suspend () -> Pair<List<String>, List<String>>): Group = try {
        val (shown, more) = lines()
        Group(title, shown, more)
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        Group(title, listOf("Couldn't ask (${e.javaClass.simpleName})"), listOf(e.toString()))
    }

    private fun watch() = listOf(
        "${Build.MANUFACTURER} ${Build.MODEL}",
        "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
        "WristLink ${BuildConfig.VERSION_NAME}"
    ) to emptyList<String>()

    private suspend fun passive(context: Context): Pair<List<String>, List<String>> {
        val can = HealthServices.getClient(context).passiveMonitoringClient.getCapabilitiesAsync().await()
        return listOf(
            names(can.supportedDataTypesPassiveMonitoring),
            "Asleep or awake: ${yesNo(UserActivityState.USER_ACTIVITY_ASLEEP in can.supportedUserActivityStates)}",
            "Noticing a fall: ${yesNo(HealthEvent.Type.FALL_DETECTED in can.supportedHealthEventTypes)}"
        ) to listOf(
            "Goals: ${names(can.supportedDataTypesPassiveGoals)}",
            "States: ${can.supportedUserActivityStates.map { it.name }.sorted().joinToString()}",
            "Events: ${can.supportedHealthEventTypes.map { it.name }.sorted().joinToString()}"
        )
    }

    private suspend fun measure(context: Context): Pair<List<String>, List<String>> {
        val can = HealthServices.getClient(context).measureClient.getCapabilitiesAsync().await()
        return listOf(names(can.supportedDataTypesMeasure)) to emptyList()
    }

    private suspend fun workouts(context: Context): Pair<List<String>, List<String>> {
        val can = HealthServices.getClient(context).exerciseClient.getCapabilitiesAsync().await()
        val kinds = can.supportedExerciseTypes.sortedBy { it.name }
        fun with(type: DataType<*, *>) = kinds.filter { type in can.getExerciseTypeCapabilities(it).supportedDataTypes }
        fun some(found: List<ExerciseType>) = when {
            found.isEmpty() -> "no"
            found.size <= 4 -> found.joinToString { it.name }
            else -> "${found.take(4).joinToString { it.name }} and ${found.size - 4} more"
        }
        val reps = with(DataType.REP_COUNT)
        val fitness = with(DataType.VO2_MAX)
        val route = with(DataType.LOCATION)
        return listOf(
            "${kinds.size} kinds of workout",
            "Counting reps: ${some(reps)}",
            "VO2 max: ${some(fitness)}",
            "GPS route: ${some(route)}",
            "Pausing by itself: ${some(kinds.filter { can.getExerciseTypeCapabilities(it).supportsAutoPauseAndResume })}"
        ) to listOf(
            "Kinds: ${kinds.joinToString { it.name }}",
            "Reps in: ${reps.joinToString { it.name }}",
            "VO2 max in: ${fitness.joinToString { it.name }}",
            "Route in: ${route.joinToString { it.name }}"
        ) + listOf(ExerciseType.STRENGTH_TRAINING, ExerciseType.RUNNING, ExerciseType.WALKING, ExerciseType.BIKING)
            .filter { it in can.supportedExerciseTypes }
            .map { "${it.name}: ${names(can.getExerciseTypeCapabilities(it).supportedDataTypes)}" }
    }

    private fun sensors(context: Context): Pair<List<String>, List<String>> {
        val all = context.getSystemService(SensorManager::class.java).getSensorList(Sensor.TYPE_ALL)
        // Android's own kinds are named "android.sensor.…"; the rest are the maker's
        val makers = all.filterNot { it.stringType.orEmpty().startsWith("android.sensor.") }
        return listOf(
            "${all.size} sensors, ${makers.size} of them Samsung's own",
            "Each heartbeat: ${yesNo(all.any { it.type == Sensor.TYPE_HEART_BEAT })}",
            "Heart rate: ${yesNo(all.any { it.type == Sensor.TYPE_HEART_RATE })}"
        ) to all.sortedBy { it.type }.map {
            "${it.name} | ${it.stringType} | ${it.type} | ${it.vendor}${if (it.isWakeUpSensor) " | wakes" else ""}"
        }
    }

    private fun installed(context: Context): Pair<List<String>, List<String>> {
        fun version(name: String) =
            runCatching { context.packageManager.getPackageInfo(name, 0).versionName }.getOrNull() ?: "not here"
        return listOf(
            "Samsung Health Platform: ${version("com.samsung.android.service.health")}",
            "Samsung Health: ${version("com.samsung.android.wear.shealth")}",
            "Health Monitor: ${version("com.samsung.android.shealthmonitor")}",
            "Health Services: ${version("com.google.android.wearable.healthservices")}"
        ) to emptyList()
    }

    private fun allowed(context: Context): Pair<List<String>, List<String>> {
        val pm = context.packageManager
        fun has(permission: String) = yesNo(context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED)
        /** Whether the system knows a permission at all, and whether an app can ask the wearer for it. */
        fun known(permission: String): String {
            val info = runCatching { pm.getPermissionInfo(permission, 0) }.getOrNull() ?: return "not on this watch"
            return when (info.protection) {
                PermissionInfo.PROTECTION_DANGEROUS -> "can be asked for"
                PermissionInfo.PROTECTION_NORMAL -> "given to any app"
                else -> "kept for the maker's apps (${info.protection})"
            }
        }
        return listOf(
            "Body sensors: ${has(Manifest.permission.BODY_SENSORS)}, in the background: ${has(Manifest.permission.BODY_SENSORS_BACKGROUND)}",
            "Activity: ${has(Manifest.permission.ACTIVITY_RECOGNITION)}",
            "Location: ${has(Manifest.permission.ACCESS_FINE_LOCATION)}"
        ) to listOf(
            "android.permission.health.READ_HEART_RATE",
            "android.permission.health.READ_OXYGEN_SATURATION",
            "android.permission.health.READ_SKIN_TEMPERATURE",
            "android.permission.health.READ_HEALTH_DATA_IN_BACKGROUND",
            "com.samsung.android.hardware.sensormanager.permission.READ_ADDITIONAL_HEALTH_DATA"
        ).map { "$it: ${known(it)}" }
    }

    private fun names(types: Set<DataType<*, *>>): String =
        // A reading and its total for a workout go by one name
        if (types.isEmpty()) "Nothing" else types.map { it.name }.distinct().sorted().joinToString()

    private fun yesNo(yes: Boolean) = if (yes) "yes" else "no"
}
