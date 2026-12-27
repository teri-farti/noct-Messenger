"""Rebuild Noct UI cues. Requires numpy, scipy and imageio-ffmpeg.
Only deterministic oscillators, filtered noise and synthetic reflections are used.
All PCM and codec pipes stay in memory.
"""
from pathlib import Path
import subprocess

from imageio_ffmpeg import get_ffmpeg_exe
import numpy as np
from scipy import signal

RATE = 16000
OUT = Path(__file__).resolve().parents[1] / "client" / "assets" / "sounds"
FFMPEG = get_ffmpeg_exe()


def adsr(t, duration, attack, decay, sustain, release):
    points = [0, attack, attack + decay, duration - release, duration]
    env = np.interp(t, points, [0, 1, sustain, sustain, 0], left=0, right=0)
    return env * env * (3 - 2 * env)


def chime(t, start, duration, hz, end=None, attack=.008):
    """Sine body, a quieter octave and a short, slightly inharmonic glint."""
    u = np.maximum(0, t - start)
    drift = (end if end is not None else hz) - hz
    phase = 2 * np.pi * (hz * u + drift * u**2 / (2 * duration))
    env = adsr(u, duration, attack, .23 * duration, .62, .55 * duration)
    body = (np.sin(phase + .16 * np.sin(2 * phase) * np.exp(-28 * u))
            + .16 * np.sin(2.003 * phase) * np.exp(-9 * u)
            + .06 * np.sin(3.018 * phase) * np.exp(-27 * u))
    return env * body


def synthesize(name, ms):
    t = np.arange(ms * RATE // 1000) / RATE
    if name == "msg_send":
        x = chime(t, 0, .076, 342, 514, .005)
    elif name == "msg_recv_active":
        x = chime(t, 0, .106, 548, 327) + .4 * chime(t, .018, .095, 275)
    elif name == "msg_recv_bg":
        x = chime(t, 0, .248, 369.99) + .72 * chime(t, .056, .211, 554.37)
    elif name == "voice_start":
        x = chime(t, 0, .087, 284, 567, .006)
    elif name == "voice_stop":
        x = chime(t, 0, .087, 567, 284, .006)
    elif name == "voice_cancel":
        noise = np.random.default_rng(7921).standard_normal(len(t))
        wind = signal.sosfilt(signal.butter(3, [150, 920], "bandpass",
                                           fs=RATE, output="sos"), noise)
        x = wind * adsr(t, .096, .014, .022, .7, .049)
        x += .24 * chime(t, 0, .090, 235, 118)
    elif name == "key_verified":
        x = (chime(t, 0, .33, 329.63) + .69 * chime(t, .024, .317, 493.88)
             + .44 * chime(t, .052, .281, 659.26))
    elif name == "call_ringtone":
        # Two breaths per cycle. The final rest outlasts the reflection tail.
        x = np.zeros_like(t)
        for onset, root in [(0.025, 293.665), (1.825, 329.628)]:
            x += .8 * chime(t, onset, 1.36, root, attack=.084)
            x += chime(t, onset + .138, 1.44, 440.0, attack=.073)
            x += .38 * chime(t, onset + .365, 1.16, 659.255, attack=.065)
        x *= .8 + .2 * np.cos(2 * np.pi * t / .6)
    else:
        raise ValueError(name)
    x = signal.sosfilt(signal.butter(3, 2450, fs=RATE, output="sos"), x)
    wet = x.copy()
    for delay, gain in [(.011, .084), (.019, .064), (.031, -.048), (.043, .033),
                        (.061, .022), (.079, -.013), (.107, .008)]:
        n = round(delay * RATE)
        if n < len(x):
            wet[n:] += x[:-n] * gain
    wet[-192:] *= np.cos(np.linspace(0, np.pi / 2, 192))**2
    return wet / np.max(np.abs(wet))


def ffmpeg(data, *args):
    return subprocess.run([FFMPEG, "-hide_banner", "-loglevel", "error", "-xerror",
                           *args, "pipe:1"], input=data, stdout=subprocess.PIPE,
                          check=True).stdout


def encode(name, ms, peak_db):
    pcm = synthesize(name, ms) * 10**(peak_db / 20)
    ogg = ffmpeg(pcm.astype("<f4").tobytes(), "-f", "f32le", "-ar", str(RATE),
                 "-ac", "1", "-i", "pipe:0", "-map_metadata", "-1", "-bitexact",
                 "-c:a", "libopus", "-application", "audio", "-frame_duration", "20",
                 "-b:a", "40k", "-vbr", "off", "-f", "ogg")
    return ogg


def verify(name, ms, ogg):
    ring = name == "call_ringtone"
    if not ogg.startswith(b"OggS") or ogg[28:38] != b"OpusHead\x01\x01":
        raise ValueError(f"{name} needs mono Ogg Opus")
    if len(ogg) >= (40000 if ring else 15000):
        raise ValueError(f"{name} exceeds budget")
    raw = ffmpeg(ogg, "-f", "ogg", "-i", "pipe:0", "-ar", str(RATE), "-f", "f32le")
    x = np.frombuffer(raw, dtype="<f4")
    peak = np.abs(x).max()
    if len(x) != ms * RATE // 1000 or not .02 < peak < .95:
        raise ValueError(f"{name} invalid duration or peak")
    if ring and np.max(np.abs(np.r_[x[:64], x[-64:]])) > .001:
        raise ValueError("Non-silent loop boundary")
    print(f"{name:18s} {ms:4d} ms  {len(ogg):5d} bytes  {20*np.log10(peak):5.1f} dBFS")


def main():
    cues = {"msg_send": (80, -17), "msg_recv_active": (120, -20),
            "msg_recv_bg": (280, -13), "voice_start": (90, -17),
            "voice_stop": (90, -17), "voice_cancel": (100, -18),
            "key_verified": (350, -14), "call_ringtone": (3600, -10)}
    pack = {}
    for name, (ms, peak) in cues.items():
        pack[name] = encode(name, ms, peak)
        verify(name, ms, pack[name])
    total = sum(map(len, pack.values()))
    if total >= 100000:
        raise ValueError("Pack exceeds 100 kB")
    OUT.mkdir(parents=True, exist_ok=True)
    for name, data in pack.items():
        (OUT / f"{name}.ogg").write_bytes(data)
    print(f"Total {total} bytes")


if __name__ == "__main__":
    main()
