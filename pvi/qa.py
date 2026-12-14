"""Measurable QA of a finished Reel. Reports facts and booleans; Salesforce (Showrunner) decides what to do.

Craft problems (length, sound, layout) are kept separate from fact problems (checked by the Fact checker agent).
"""
from __future__ import annotations

import json
import re
import subprocess
from pathlib import Path
from typing import Any, Dict, List

MIN_S, MAX_S = 20.0, 90.0    # platform-safe bounds; the story sets the length (owner's rule)


def probe(mp4: Path) -> Dict[str, Any]:
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries",
                          "format=duration,size:stream=codec_type,width,height,r_frame_rate", "-of", "json", str(mp4)],
                         capture_output=True, text=True, check=True).stdout
    return json.loads(out)


def volume(mp4: Path) -> Dict[str, float]:
    err = subprocess.run(["ffmpeg", "-hide_banner", "-i", str(mp4), "-af", "volumedetect", "-vn", "-f", "null", "-"],
                         capture_output=True, text=True).stderr
    mean = re.search(r"mean_volume: ([-\d.]+) dB", err)
    peak = re.search(r"max_volume: ([-\d.]+) dB", err)
    return {"mean_db": float(mean.group(1)) if mean else -99.0, "max_db": float(peak.group(1)) if peak else -99.0}


def black_seconds(mp4: Path) -> float:
    err = subprocess.run(["ffmpeg", "-hide_banner", "-i", str(mp4), "-vf", "blackdetect=d=0.4:pix_th=0.06", "-an",
                          "-f", "null", "-"], capture_output=True, text=True).stderr
    return round(sum(float(x) for x in re.findall(r"black_duration:([\d.]+)", err)), 2)


def check(mp4: Path, render_report: Dict[str, Any], voice_engines: List[str], fit: Dict[str, Any],
          speech_ratio: float) -> Dict[str, Any]:
    p = probe(mp4)
    streams = p.get("streams", [])
    v = next((s for s in streams if s.get("codec_type") == "video"), {})
    has_audio = any(s.get("codec_type") == "audio" for s in streams)
    dur = float(p.get("format", {}).get("duration", 0))
    vol = volume(mp4) if has_audio else {"mean_db": -99.0, "max_db": -99.0}
    black = black_seconds(mp4)
    issues: List[str] = []
    checks = {
        "size_ok": v.get("width") == 1080 and v.get("height") == 1920,
        "duration_ok": MIN_S <= dur <= MAX_S,
        "in_target": 25.0 <= dur <= 80.0,
        "audio_ok": has_audio and vol["mean_db"] > -35 and vol["max_db"] > -6,
        "voice_coverage_ok": speech_ratio >= 0.55,
        "no_black": black < 0.5,
        "layout_ok": not render_report.get("overflow"),
        "no_page_errors": not render_report.get("errors"),
        "hook_by_3s": bool(fit.get("hook_by_3s")),
        "primary_voice": all(e == "gemini" for e in voice_engines),
    }
    msgs = {
        "size_ok": "video is not 1080x1920", "duration_ok": f"duration {dur:.1f}s outside {MIN_S}-{MAX_S}s",
        "audio_ok": f"audio too quiet or missing ({vol})", "voice_coverage_ok": f"too little speech ({speech_ratio:.0%})",
        "no_black": f"{black}s of black frames", "layout_ok": f"text overflow: {render_report.get('overflow')[:3]}",
        "no_page_errors": f"render errors: {render_report.get('errors')[:2]}", "hook_by_3s": "hook not in first 3s",
        "primary_voice": "fallback voice (Kokoro) used: hold, don't post",
    }
    for k, ok in checks.items():
        if not ok and k in msgs:
            issues.append(msgs[k])
    blocking = [k for k in ("size_ok", "duration_ok", "audio_ok", "no_black", "no_page_errors", "hook_by_3s") if not checks[k]]
    return {"duration": round(dur, 2), "bytes": int(p.get("format", {}).get("size", 0)), **checks, **vol,
            "black_s": black, "speech_ratio": speech_ratio, "issues": issues, "craft_pass": not blocking,
            "blocking": blocking}
