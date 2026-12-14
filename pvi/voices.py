"""Voices: Gemini TTS (Indian English / Hinglish, fixed voice per character) -> Kokoro (local) as last resort.

Voice choices are master data in Salesforce (Character__c.Gemini_Voice__c / Kokoro_Voice__c); DEFAULTS below are
used only if Salesforce has none. If any line falls back to Kokoro, the result says so and the episode is held
(not posted) — a weak voice is worse than a day off.
Tests and samples never call Gemini (owner rule): pass engine="kokoro" or a fake client.
"""
from __future__ import annotations

import base64
import json
import re
import time
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Dict, List, Optional, Sequence

import numpy as np

from . import ROOT, env

SR = 24000
GEMINI_MODELS = ("gemini-3.8-flash-tts", "gemini-3.8-flash-lite-tts", "gemini-2.5-flash-preview-tts")

DEFAULTS: Dict[str, Dict[str, object]] = {
    "papa":     {"gemini": "Algenib", "kokoro": "hm_omega", "speed": 1.0,
                 "persona": "a jolly, gullible 55-year-old Indian dad who trusts everyone"},
    "mummy":    {"gemini": "Gacrux", "kokoro": "hf_alpha", "speed": 1.0,
                 "persona": "a calm, dry, savage 48-year-old Indian mom"},
    "chintu":   {"gemini": "Puck", "kokoro": "hm_psi", "speed": 1.08,
                 "persona": "a quick, friendly 20-year-old Indian college student explaining tech simply"},
    "bua":      {"gemini": "Autonoe", "kokoro": "hf_beta", "speed": 1.05,
                 "persona": "a loud, dramatic Indian aunty who loves gossip"},
    "narrator": {"gemini": "Charon", "kokoro": "bm_george", "speed": 1.08,
                 "persona": "a punchy Indian news-style narrator"},
    "scammer":  {"gemini": "Orus", "kokoro": "bm_lewis", "speed": 1.08,
                 "persona": "a smooth, fake-polite Indian call-centre scammer"},
    "scammer_f": {"gemini": "Kore", "kokoro": "bf_emma", "speed": 1.08,
                  "persona": "a sweet-talking fake customer-care agent"},
}


@dataclass
class VoiceResult:
    paths: List[Path]
    durations: List[float]
    engines: List[str]                       # per line: "gemini:<model>" or "kokoro"
    notes: List[str] = field(default_factory=list)

    @property
    def fallback_used(self) -> bool:
        return any(e == "kokoro" for e in self.engines)


class GeminiQuota(RuntimeError):
    pass


def style_prompt(who: str, emotion: Optional[str], text: str, cast: Dict[str, Dict[str, object]]) -> str:
    """Short 'Say ...: text' form (Google's documented TTS style). Long instructions get read aloud."""
    mood = (emotion or "").strip().lower()
    if mood in ("neutral", "natural") or not re.fullmatch(r"[a-z][a-z -]{0,23}", mood):
        mood = ""
    return f"Say {mood + ', ' if mood else ''}at a brisk, natural pace, in an Indian English accent: {text}"


def max_seconds(text: str) -> float:
    """Generous ceiling for how long a line can take to say; longer audio means the model read extra words."""
    words = max(1, len(text.split()))
    return 4.0 + words * 0.8


def compress_pauses(a: np.ndarray, keep: float = 0.18, thr: float = 0.012, win: float = 0.02) -> np.ndarray:
    """Shorten silences inside a line to `keep` seconds. TTS models add long dramatic gaps; comedy wants pace."""
    n = int(win * SR)
    if len(a) < n * 4:
        return a
    frames = len(a) // n
    loud = np.abs(a[: frames * n]).reshape(frames, n).max(axis=1) > thr
    keep_frames = max(1, int(keep / win))
    out, i = [], 0
    while i < frames:
        j = i
        while j < frames and loud[j] == loud[i]:
            j += 1
        seg = a[i * n: j * n]
        if not loud[i] and (j - i) > keep_frames:
            half = keep_frames * n // 2
            seg = np.concatenate([seg[:half], seg[-half:]])   # keep both edges so words don't clip
        out.append(seg)
        i = j
    out.append(a[frames * n:])
    return np.concatenate(out).astype(np.float32)


class GeminiTTS:
    def __init__(self, keys: Sequence[str], opener: Callable = None, sleep: Callable = time.sleep):
        self.keys = list(keys)
        self.opener = opener or urllib.request.urlopen
        self.sleep = sleep
        self.dead: set = set()          # (key_index, model) exhausted for this run

    def speak(self, prompt: str, voice: str) -> np.ndarray:
        last = None
        for model in GEMINI_MODELS:
            for ki, key in enumerate(self.keys):
                if (ki, model) in self.dead:
                    continue
                body = json.dumps({
                    "contents": [{"parts": [{"text": prompt}]}],
                    "generationConfig": {"responseModalities": ["AUDIO"], "speechConfig": {
                        "voiceConfig": {"prebuiltVoiceConfig": {"voiceName": voice}}}},
                }).encode()
                req = urllib.request.Request(
                    f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent",
                    data=body, headers={"Content-Type": "application/json", "x-goog-api-key": key})
                try:
                    with self.opener(req, timeout=90) as r:
                        res = json.loads(r.read())
                    part = res["candidates"][0]["content"]["parts"][0]["inlineData"]["data"]
                    pcm = np.frombuffer(base64.b64decode(part), dtype="<i2").astype(np.float32) / 32768.0
                    if len(pcm) < SR * 0.2:
                        raise ValueError("audio too short")
                    return pcm
                except urllib.error.HTTPError as e:
                    msg = e.read().decode("utf-8", "replace")[:300]
                    last = GeminiQuota(f"{model} key{ki + 1}: HTTP {e.code} {msg}")
                    if e.code in (429, 403, 404, 400):
                        self.dead.add((ki, model))   # quota/permission/model gone: don't hammer it again
                    else:
                        self.sleep(2)
                except (KeyError, IndexError, ValueError, urllib.error.URLError, TimeoutError) as e:
                    last = GeminiQuota(f"{model} key{ki + 1}: {e}")
        raise last or GeminiQuota("no Gemini keys")


class KokoroTTS:
    _k = None

    def __init__(self, model_dir: Path = ROOT / "models"):
        self.model_dir = Path(model_dir)

    def speak(self, text: str, voice: str, speed: float = 1.0) -> np.ndarray:
        if KokoroTTS._k is None:
            from kokoro_onnx import Kokoro
            KokoroTTS._k = Kokoro(str(self.model_dir / "kokoro-v1.0.onnx"), str(self.model_dir / "voices-v1.0.bin"))
        a, sr = KokoroTTS._k.create(text, voice=voice, speed=speed, lang="en-us")
        a = np.asarray(a, dtype=np.float32)
        if sr != SR:
            idx = np.arange(0, len(a), sr / SR)
            a = np.interp(idx, np.arange(len(a)), a).astype(np.float32)
        return a


def trim(a: np.ndarray, thr: float = 0.01) -> np.ndarray:
    nz = np.where(np.abs(a) > thr)[0]
    if len(nz) == 0:
        return a
    s, e = max(0, nz[0] - int(0.03 * SR)), min(len(a), nz[-1] + int(0.06 * SR))
    return a[s:e]


def synthesize(lines: Sequence[Dict], out_dir: Path, cast: Optional[Dict[str, Dict[str, object]]] = None,
               engine: str = "auto", gemini: Optional[GeminiTTS] = None, kokoro: Optional[KokoroTTS] = None
               ) -> VoiceResult:
    """lines: [{"who","text","emotion"}]. engine: auto (Gemini then Kokoro) | kokoro."""
    import soundfile as sf
    cast = {**DEFAULTS, **(cast or {})}
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    if engine == "auto" and gemini is None:
        keys = env.gemini_keys()
        gemini = GeminiTTS(keys) if keys else None
    kokoro = kokoro or KokoroTTS()
    paths, durs, engines, notes = [], [], [], []
    gem_broken = False
    for i, ln in enumerate(lines):
        who = ln.get("who", "narrator")
        v = cast.get(who, DEFAULTS["narrator"])
        text = str(ln["text"]).replace("*", "")
        audio, used = None, None
        if engine == "auto" and gemini and not gem_broken:
            try:
                for attempt, prompt in enumerate((style_prompt(who, ln.get("emotion"), text, cast), text)):
                    cand = compress_pauses(trim(gemini.speak(prompt, str(v["gemini"]))))
                    secs = len(cand) / SR
                    if secs <= max_seconds(text):
                        audio, used = cand, "gemini"
                        break
                    notes.append(f"line {i}: Gemini audio {secs:.1f}s too long for {len(text.split())} words"
                                 f"{'; retrying plain' if attempt == 0 else '; using Kokoro'}")
            except GeminiQuota as e:
                notes.append(f"line {i}: Gemini failed ({str(e)[:160]}); using Kokoro")
                gem_broken = True       # circuit breaker: don't retry Gemini for the rest of this episode
        if audio is None:
            audio = kokoro.speak(text, str(v["kokoro"]), float(v.get("speed", 1.0)))
            used = "kokoro"
        audio = compress_pauses(trim(audio))
        p = out_dir / f"v_{i:02d}.wav"
        sf.write(str(p), audio, SR)
        paths.append(p)
        durs.append(round(len(audio) / SR, 3))
        engines.append(used)
    return VoiceResult(paths, durs, engines, notes)


def retime(paths: Sequence[Path], factor: float) -> List[float]:
    """Speed every line up by factor (<=1.25) with ffmpeg atempo (keeps pitch). Returns new durations."""
    import subprocess
    import soundfile as sf
    out = []
    for p in paths:
        tmp = Path(p).with_suffix(".fast.wav")
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", str(p), "-filter:a", f"atempo={factor:.3f}",
                        "-ar", str(SR), str(tmp)], check=True)
        tmp.replace(p)
        a, _ = sf.read(str(p))
        out.append(round(len(a) / SR, 3))
    return out
