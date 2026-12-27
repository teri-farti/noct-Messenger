package org.noct.noct

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.PowerManager

@Suppress("DEPRECATION")
class VoiceRoute(context: Context) : SensorEventListener {
    private val audio = context.getSystemService(AudioManager::class.java)
    private val sensors = context.getSystemService(SensorManager::class.java)
    private val power = context.getSystemService(PowerManager::class.java)
    private var screen: PowerManager.WakeLock? = null
    private var previousMode: Int? = null
    private var speaker = false

    fun start() {
        if (previousMode != null) return
        previousMode = audio.mode
        speaker = audio.isSpeakerphoneOn
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        route(false)
        val sensor = sensors.getDefaultSensor(Sensor.TYPE_PROXIMITY) ?: return
        if (sensors.registerListener(this, sensor, SensorManager.SENSOR_DELAY_NORMAL) &&
            power.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)) {
            screen = power.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "noct:voice")
            screen?.acquire(125000L)
        }
    }

    fun stop() {
        val mode = previousMode ?: return
        previousMode = null
        sensors.unregisterListener(this)
        screen?.let { if (it.isHeld) it.release() }
        screen = null
        if (Build.VERSION.SDK_INT >= 31) audio.clearCommunicationDevice()
        else audio.isSpeakerphoneOn = speaker
        audio.mode = mode
    }

    private fun route(near: Boolean) {
        if (previousMode == null) return
        val headset = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any {
            it.type in setOf(AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
                AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_WIRED_HEADSET,
                AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_USB_HEADSET,
                AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_HEARING_AID)
        }
        if (Build.VERSION.SDK_INT >= 31) {
            if (headset) {
                audio.clearCommunicationDevice()
                return
            }
            val type = if (near) AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
                       else AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
            audio.availableCommunicationDevices.firstOrNull { it.type == type }
                ?.let { audio.setCommunicationDevice(it) }
        } else audio.isSpeakerphoneOn = !near && !headset
    }

    override fun onSensorChanged(event: SensorEvent) {
        route(event.values[0] < minOf(5f, event.sensor.maximumRange))
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
}
