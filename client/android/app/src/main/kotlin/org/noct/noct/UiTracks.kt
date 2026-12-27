package org.noct.noct

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build

// Fixed, public UI samples only. Keep the notification stream separate from
// the communication device, so ringing never inherits earpiece routing.
class UiTracks {
    private val tracks = mutableMapOf<String, AudioTrack>()

    fun load(name: String, pcm: ByteArray) {
        require(pcm.size in 2..128000 && pcm.size % 2 == 0)
        val attributes = AudioAttributes.Builder()
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .setUsage(if (name == "call_ringtone") AudioAttributes.USAGE_NOTIFICATION_RINGTONE
                      else AudioAttributes.USAGE_NOTIFICATION)
            .build()
        val format = AudioFormat.Builder()
            .setSampleRate(16000)
            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .build()
        val builder = AudioTrack.Builder()
            .setAudioAttributes(attributes)
            .setAudioFormat(format)
            .setTransferMode(AudioTrack.MODE_STATIC)
            .setBufferSizeInBytes(pcm.size)
        if (Build.VERSION.SDK_INT >= 26) {
            builder.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
        }
        val track = builder.build()
        try {
            check(track.write(pcm, 0, pcm.size) == pcm.size)
            if (name == "call_ringtone") {
                check(track.setLoopPoints(0, pcm.size / 2, -1) == AudioTrack.SUCCESS)
            }
            tracks.put(name, track)?.release()
        } catch (e: RuntimeException) {
            track.release()
            throw e
        }
    }

    fun stop(name: String) {
        tracks[name]?.let {
            it.pause()
            it.stop()
        }
    }

    fun play(name: String) {
        val track = tracks[name] ?: return
        stop(name)
        check(track.setPlaybackHeadPosition(0) == AudioTrack.SUCCESS)
        track.play()
    }

    fun release() {
        tracks.values.forEach { it.release() }
        tracks.clear()
    }
}
