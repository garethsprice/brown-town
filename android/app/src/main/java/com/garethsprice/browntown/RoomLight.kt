package com.garethsprice.browntown

import android.content.Context
import android.content.res.Configuration
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.LifecycleStartEffect
import java.time.LocalTime

/** Decides whether a room is dark. The gap between the limits stops it flickering at the edge. */
class Darkness {
    /** Dark until the sensor says otherwise, so opening the app never lights up a bedroom. */
    var isDark = true
        private set

    fun update(lux: Float): Boolean {
        isDark = if (isDark) lux < LIGHT_ABOVE else lux < DARK_BELOW
        return isDark
    }

    companion object {
        /** About a phone's own glow, or a night light. A bedside lamp gives 30 or more. */
        const val DARK_BELOW = 8f
        const val LIGHT_ABOVE = 25f
    }
}

@Composable
fun rememberIsRoomDark(): Boolean {
    val context = LocalContext.current
    val darkness = remember { Darkness() }
    var isDark by remember { mutableStateOf(true) }
    LifecycleStartEffect(Unit) {
        val sensors = context.getSystemService(SensorManager::class.java)
        val light = sensors.getDefaultSensor(Sensor.TYPE_LIGHT)
        val listener = object : SensorEventListener {
            override fun onSensorChanged(event: SensorEvent) {
                isDark = darkness.update(event.values[0])
            }

            override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) = Unit
        }
        val hasSensor = light != null &&
            sensors.registerListener(listener, light, SensorManager.SENSOR_DELAY_UI)
        if (!hasSensor) isDark = isProbablyNight(context)
        onStopOrDispose { sensors.unregisterListener(listener) }
    }
    return isDark
}

/** For the few phones and tablets without a light sensor. */
private fun isProbablyNight(context: Context): Boolean {
    val mode = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
    return mode == Configuration.UI_MODE_NIGHT_YES || LocalTime.now().hour.let { it >= 21 || it < 6 }
}
