"""Produce one Reel from an approved script: scenes -> voices -> timeline -> frames -> mix -> QA -> MP4 + cover.

Pure execution: every decision (topic, script, approve/hold/remake) is made in Salesforce. This returns facts.
"""
from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional

from . import cast as castmod, director, render, script as scriptmod, voices
from .audio import mix, mux
from .images import ImageClient, ImageError, SafetyBlocked
from .ledger import BudgetExceeded
from .qa import check


@dataclass
class Options:
    voice_engine: str = "auto"         # auto | kokoro
    draw_scenes: bool = True           # False: use placeholders (offline tests)
    scenes_dir: Optional[Path] = None  # reuse already drawn scenes
    max_speedup: float = 1.25
    final: bool = False                # True: Gemini voices only (after approval). False: preview with the free voice
    voice_cache: Optional[Path] = None # Gemini lines already bought are reused


# Gemini reads a little slower than Kokoro. Used to predict the final length from a free preview, so a too-long story
# goes back to the writer before any Gemini call. Measured on the same scripts voiced both ways (Dec 2026):
# digital arrest 66.5 s -> 72.2 s (x1.09), Instagram identity theft 63.7 s -> 70.2 s (x1.10). The old guess (1.3)
# rejected scripts that fit.
GEMINI_PACE = 1.10


def seed_of(s: Dict[str, Any]) -> int:
    return int(hashlib.sha1(json.dumps(s.get("hook", "")).encode()).hexdigest()[:6], 16)


def draw_scenes(s: Dict[str, Any], out: Path, client: ImageClient, log: Callable[[str], None]) -> Dict[str, str]:
    """Draw each scene with only its characters' refs. Returns {scene_id: "ok"|"blocked"|"failed"|"budget"}."""
    status = {}
    seed = seed_of(s)
    used = {b.get("scene") for b in s.get("beats", []) if b.get("c") in ("hook", "scene")}
    for sc in s.get("scenes", []):
        if sc["id"] not in used:
            status[sc["id"]] = "unused"
            log(f"scene {sc['id']} not used by any beat: not drawn")
            continue
        dst = out / f"{sc['id']}.png"
        if dst.exists():
            status[sc["id"]] = "ok"
            continue
        prompt, refs = castmod.scene_prompt(sc["action"], sc.get("characters", []))
        try:
            client.generate(prompt, dst, refs=refs, size=(896, 1600), seed=seed % 997)
            status[sc["id"]] = "ok"
        except SafetyBlocked:
            status[sc["id"]] = "blocked"
            log(f"scene {sc['id']} blocked by the safety filter: replaced, not reworded")
        except BudgetExceeded as e:
            status[sc["id"]] = "budget"
            log(str(e))
        except ImageError as e:
            status[sc["id"]] = "failed"
            log(f"scene {sc['id']} failed: {str(e)[:200]}")
    return status


def substitute_missing(s: Dict[str, Any], status: Dict[str, str]) -> List[str]:
    """Design around missing scenes: reuse the closest drawn scene with the same characters, else any drawn scene.

    If no scene exists at all, scene beats fall back to placeholder art and the episode cannot pass (reported).
    """
    ok = [sc for sc in s.get("scenes", []) if status.get(sc["id"]) == "ok"]
    notes = []
    by_id = {sc["id"]: sc for sc in s.get("scenes", [])}
    for b in s["beats"]:
        sid = b.get("scene")
        if sid and status.get(sid) != "ok":
            want = set(by_id.get(sid, {}).get("characters", []))
            best = max(ok, key=lambda sc: len(want & set(sc.get("characters", []))), default=None)
            if best:
                b["scene"] = best["id"]
                notes.append(f"beat {b['c']}: scene {sid} -> {best['id']}")
    return notes


def produce(s: Dict[str, Any], out_dir: Path, opts: Options = Options(), cast_voices: Optional[Dict] = None,
            image_client: Optional[ImageClient] = None, log: Callable[[str], None] = print,
            progress: Optional[Callable[[str], None]] = None) -> Dict[str, Any]:
    step = progress or (lambda t: None)
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    errs = scriptmod.validate(s)
    if errs:
        return {"ok": False, "stage": "validate", "issues": errs}
    s = json.loads(json.dumps(s))
    # voices first: they are free in previews, and nothing else is spent if the story doesn't fit
    lines = scriptmod.all_lines(s)
    engine = "gemini" if opts.final else opts.voice_engine
    step(f"Making the voices ({len(lines)} lines, {'Gemini' if opts.final else 'free draft voice'})")
    try:
        vr = voices.synthesize(lines, out / "voice", cast=cast_voices, engine=engine, cache_dir=opts.voice_cache)
    except voices.GeminiIncomplete as e:
        log(f"final voice incomplete: {e}")
        return {"ok": False, "stage": "voice", "issues": [str(e)]}
    durs = vr.durations
    for n in vr.notes:
        log(n)
    log("voices: " + ", ".join(f"{w.get('who')}:{e}:{d:.1f}s" for w, e, d in zip(lines, vr.engines, durs))
        + f" (total {sum(durs):.1f}s)")
    if not opts.final and vr.engines and all(e == "kokoro" for e in vr.engines):
        pred = director.fit_report(director.build(s, [d * GEMINI_PACE for d in durs]))
        log(f"predicted final length with Gemini voices: {pred['duration']:.0f}s")
        if pred["speed_needed"] + 0.01 > opts.max_speedup:
            return {"ok": False, "stage": "fit", "issues": [
                f"the final voice would run about {pred['duration']:.0f}s, over the 90 s limit: tighten the story"],
                "fit": pred, "voice_engines": vr.engines, "voice_durations": durs}
    tl = director.build(s, durs)
    fit = director.fit_report(tl)
    if fit["speed_needed"] > 1.0:
        factor = fit["speed_needed"] + 0.01
        if factor <= opts.max_speedup:
            durs = voices.retime(vr.paths, factor)
            tl = director.build(s, durs)
            fit = director.fit_report(tl)
            log(f"voices sped up x{factor:.2f} to fit")
        else:
            return {"ok": False, "stage": "fit", "issues": [f"script too long: {fit['duration']:.1f}s needs x{factor:.2f}"
                                                           " speed-up; shorten it"], "fit": fit,
                    "voice_engines": vr.engines, "voice_durations": durs, "voice_notes": vr.notes}
    # scenes (reused from the preview when the factory passes the same scenes_dir)
    scenes = Path(opts.scenes_dir) if opts.scenes_dir else out / "scenes"
    scenes.mkdir(parents=True, exist_ok=True)
    status: Dict[str, str] = {}
    sub_notes: List[str] = []
    if opts.draw_scenes:
        step("Drawing the scenes")
        status = draw_scenes(s, scenes, image_client or ImageClient(), log)
        sub_notes = substitute_missing(s, status)
        if sub_notes:
            tl = director.build(s, durs)      # same voice timing, swapped scene pictures
            fit = director.fit_report(tl)
    step(f"Rendering the video ({fit['duration']:.0f} s)")
    page = render.prepare(tl, out / "page", scenes_dir=scenes)
    silent = out / "silent.mp4"
    cover = out / "cover.jpg"
    rr = render.render(page, mp4=silent, cover=cover, cover_t=min(1.2, tl["beats"][0]["dur"] - 0.2))
    step("Mixing music and sound")
    wav = out / "mix.wav"
    mx = mix(tl["END"], tl["VO"], vr.paths, tl["CUES"], wav, seed=seed_of(s))
    final = out / "reel.mp4"
    mux(silent, wav, final)
    step("Quality check")
    q = check(final, rr, vr.engines, fit, mx["speech_ratio"])
    if any(v not in ("ok", "unused") for v in status.values()):
        q["issues"].append(f"scenes not drawn: {status}")
        if not any(v == "ok" for v in status.values()):
            q["craft_pass"] = False
            q["blocking"].append("no_scenes")
    (out / "timeline.json").write_text(json.dumps(tl, ensure_ascii=False, indent=1))
    result = {"ok": True, "stage": "done", "mp4": str(final), "cover": str(cover), "qa": q, "fit": fit,
              "voice_engines": vr.engines, "voice_notes": vr.notes, "scene_status": status,
              "scene_substitutions": sub_notes, "duration": q["duration"]}
    (out / "result.json").write_text(json.dumps(result, ensure_ascii=False, indent=1))
    return result
