"""Sound: code-made music bed (no licences needed) + SFX + voices, ducked under speech, loudness-normalised."""
from __future__ import annotations

import subprocess
import wave
from pathlib import Path
from typing import Dict, List, Sequence

import numpy as np

SR = 44100


def _tone(f, dur, dec, amp=.3):
    t = np.arange(int(dur * SR)) / SR
    return np.sin(2 * np.pi * f * t) * np.exp(-t * dec) * amp


def _air(rng, dur, amp, lo=150.0, hi=900.0):
    """Soft air whoosh: noise kept to a low band (no hiss above ~1 kHz, which sounds like sparks), swelling in and out."""
    n = int(dur * SR)
    spec = np.fft.rfft(rng.standard_normal(n))
    f = np.fft.rfftfreq(n, 1 / SR)
    band = np.clip((f - lo) / lo, 0, 1) * np.exp(-((np.maximum(f - hi, 0)) / (hi * .5)) ** 2)
    x = np.fft.irfft(spec * band, n)
    x = x / (np.max(np.abs(x)) or 1.0)
    return x * np.hanning(n) * amp


def sfx_bank(rng) -> Dict[str, np.ndarray]:
    noise = lambda dur, dec, amp: rng.standard_normal(int(dur * SR)) * np.exp(-np.arange(int(dur * SR)) / (SR * dec)) * amp
    n = lambda d: int(d * SR)
    return {
        "boom": _tone(55, .9, 4, 1.0) + np.pad(_air(rng, .3, .3, 40.0, 250.0), (0, n(.9) - n(.3))),   # deep thud, no static crack
        "whoosh": _air(rng, .45, .22),
        "swoosh": _air(rng, .3, .14),
        "pop": _tone(880, .12, 40) + _tone(1320, .12, 50, .15),
        "ding": _tone(1318, .8, 5, .3) + _tone(1976, .8, 6, .15),
        "lock": _air(rng, .1, .25, 200.0, 1200.0) + _tone(300, .1, 40, .4),
        "scan": np.concatenate([_tone(1200 + 200 * i, .08, 30, .15) for i in range(6)]),
        "alarm": np.concatenate([_tone(880, .18, 3, .25), _tone(660, .18, 3, .25)] * 2),
        "tick": _tone(1500, .03, 120, .1),
        "ring": np.concatenate([np.concatenate([_tone(1000, .4, 1, .18) * (np.sin(np.arange(n(.4)) / SR * 2 * np.pi * 20) > 0),
                                                np.zeros(n(.2))])] * 2),
    }


# a few moods; the episode seed picks one so not every Reel sounds the same
MOODS = [
    {"bpm": 108, "roots": [55, 43.65, 49, 41.2]},
    {"bpm": 100, "roots": [49, 41.2, 43.65, 36.7]},
    {"bpm": 116, "roots": [41.2, 49, 55, 49]},
    {"bpm": 96, "roots": [43.65, 55, 49, 41.2]},
]


def music(end: float, seed: int) -> np.ndarray:
    rng = np.random.default_rng(seed)
    mood = MOODS[seed % len(MOODS)]
    N = int(end * SR)
    m = np.zeros(N)
    beat = 60 / mood["bpm"]
    t = np.arange(int(.3 * SR)) / SR
    kick = np.sin(2 * np.pi * (110 * np.exp(-t * 30) + 48) * t) * np.exp(-t * 10) * .9
    noise = lambda dur, dec, amp: rng.standard_normal(int(dur * SR)) * np.exp(-np.arange(int(dur * SR)) / (SR * dec)) * amp
    sn = _air(rng, .18, .2, 120.0, 600.0) + _tone(190, .18, 25, .22)   # soft snare: no hiss (owner: static sounds like sparks)

    def put(x, at, g=1.0):
        s = int(at * SR)
        k = min(len(x), N - s)
        if k > 0:
            m[s:s + k] += x[:k] * g

    i = 0
    while i * beat < end:
        at = i * beat
        bar = (i // 4) % 4
        root = mood["roots"][bar]
        put(kick if i % 2 == 0 else sn, at)
        bt = np.arange(int(beat * .9 * SR)) / SR
        put((np.sin(2 * np.pi * root * bt) + .3 * np.sin(4 * np.pi * root * bt)) * np.exp(-bt * 4) * .1, at)   # round bass, not buzzy
        if i % 2 == 0:
            put(sum(_tone(root * h, beat * 1.9, 1.2, .02) for h in (4, 5, 6)), at)
        i += 1
    # fade in/out
    fade = int(.6 * SR)
    m[:fade] *= np.linspace(0, 1, fade)
    m[-fade:] *= np.linspace(1, 0, fade)
    return m


def load_wav(p: Path) -> np.ndarray:
    import soundfile as sf
    a, sr = sf.read(str(p), dtype="float32")
    if a.ndim > 1:
        a = a.mean(axis=1)
    if sr != SR:
        idx = np.arange(0, len(a), sr / SR)
        a = np.interp(idx, np.arange(len(a)), a)
    return a


def mix(end: float, vo: Sequence[Sequence[float]], voice_paths: Sequence[Path], cues: Sequence[Sequence],
        out_wav: Path, seed: int = 0) -> Dict[str, float]:
    N = int(end * SR)
    rng = np.random.default_rng(seed)
    fx, voice = np.zeros(N), np.zeros(N)
    bank = sfx_bank(rng)

    def put(buf, at, x, g=1.0):
        s = int(at * SR)
        k = min(len(x), N - s)
        if k > 0 and s >= 0:
            buf[s:s + k] += x[:k] * g

    for name, at in cues:
        if name in bank:
            put(fx, at, bank[name])
    for idx, at in vo:
        put(voice, at + .02, load_wav(voice_paths[int(idx)]))
    m = music(end, seed)
    env = np.convolve((np.abs(voice) > .01).astype(float), np.ones(int(.15 * SR)) / int(.15 * SR), "same")
    pk = np.max(np.abs(voice)) or 1.0
    voice = voice / pk * .9
    a = np.tanh((m * (.45 - .32 * np.clip(env * 3, 0, 1)) + fx * .8 + voice * 1.3) * 1.05) * .92
    out_wav = Path(out_wav)
    with wave.open(str(out_wav), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(SR)
        f.writeframes((np.clip(a, -1, 1) * 32767).astype(np.int16).tobytes())
    speech = float((env > .05).mean())
    return {"speech_ratio": round(speech, 3)}


def mux(video: Path, wav: Path, out: Path) -> None:
    """Mux and normalise loudness to about -14 LUFS (typical for Reels/Shorts)."""
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", str(video), "-i", str(wav),
                    "-filter:a", "loudnorm=I=-14:TP=-1.5:LRA=11", "-c:v", "copy", "-c:a", "aac", "-b:a", "192k",
                    "-ar", "44100", "-shortest", "-movflags", "+faststart", str(out)], check=True)
