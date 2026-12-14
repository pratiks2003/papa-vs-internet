"""Director: script + voice durations -> a timeline the HTML engine plays frame by frame.

All timing lives here (pure Python, unit-tested); the JS engine only draws what the timeline says.
"""
from __future__ import annotations

import copy
from typing import Any, Dict, List, Sequence

from .script import FX_RE

GAP = 0.12         # silence between lines
LEAD = 0.10        # silence at the start of a beat
TAIL = 0.28        # breathing room at the end of a beat
MIN_BEAT = 1.6
HOOK_MIN = 2.4     # the hook text must sit on screen long enough to read
END_CARD = 1.2     # last beat (tip / CTA) holds a little longer
TARGET = (25.0, 85.0)   # the story sets the length; speed up only past 85 s (90 s platform cap)

CUE_FOR = {"hook": "boom", "call": "ring", "upi": "lock", "news": "whoosh", "tip": "ding",
           "explain_title": "swoosh", "split": "whoosh"}


def build(script: Dict[str, Any], durations: Sequence[float]) -> Dict[str, Any]:
    """durations: one per voiced line, in script order (seconds)."""
    s = copy.deepcopy(script)
    t = 0.0
    vo: List[List[float]] = []          # [line_index, start_time]
    cues: List[List[Any]] = []          # [name, time]
    out_beats = []
    li = 0
    n_beats = len(s["beats"])
    for bi, b in enumerate(s["beats"]):
        start = t
        lt = LEAD
        lines = []
        for ln in b.get("lines") or []:
            d = float(durations[li])
            lines.append({**ln, "i": li, "t0": round(lt, 3), "t1": round(lt + d, 3)})
            vo.append([li, round(start + lt, 3)])
            lt += d + GAP
            li += 1
        dur = (lt - GAP + TAIL) if lines else float(b.get("hold", 2.0))
        if b["c"] == "hook":
            dur = max(dur, HOOK_MIN)
        if bi == n_beats - 1:
            dur += END_CARD
        dur = round(max(dur, MIN_BEAT), 3)
        fx = []
        for f in b.get("fx") or []:
            m = FX_RE.match(f)
            name, at = m.group(1), m.group(2)
            if at is None:
                ft = 0.0
            elif at == "end":
                ft = max(0.0, dur - TAIL - 0.2)
            else:
                ft = lines[int(at)]["t0"] if lines else 0.0
            fx.append({"fx": name, "t": round(ft, 3)})
            if name == "stop":
                cues.append(["alarm", round(start + ft, 3)])
            elif name == "punch":
                cues.append(["whoosh", round(start + ft, 3)])
            elif name == "shake":
                cues.append(["boom", round(start + ft, 3)])
        data = b.get("data") or {}
        _time_component(b["c"], data, lines, dur, start, cues)
        cue = CUE_FOR.get(b["c"])
        if cue:
            cues.append([cue, round(start + (0.1 if b["c"] == "hook" else 0.0), 3)])
        # ordinary scene changes stay silent: a sound on every cut gets irritating
        out_beats.append({"c": b["c"], "start": round(start, 3), "dur": dur, "lines": lines, "data": data,
                          "scene": b.get("scene"), "fx": fx, "sticker": b.get("sticker")})
        t = start + dur
    return {"END": round(t, 3), "beats": out_beats, "VO": vo, "CUES": sorted(cues, key=lambda c: c[1]),
            "hook": s.get("hook", ""), "news": s.get("news"), "kind": s.get("kind")}


def _time_component(c: str, data: Dict[str, Any], lines: List[Dict[str, Any]], dur: float, start: float,
                    cues: List[List[Any]]) -> None:
    """Give timed elements (chat messages, SMS, notifications, diagram steps) a local time 't'."""
    def line_t(k):
        if lines and k is not None and 0 <= k < len(lines):
            return lines[k]["t0"]
        return None

    if c in ("chat", "sms", "notifications"):
        items = data.get("messages") or data.get("items") or []
        n = len(items)
        auto = 0.25
        for j, m in enumerate(items):
            lt = line_t(m.get("at"))
            if lt is None:
                # spread un-anchored items across the first 70% of the beat
                lt = auto + j * max(0.35, (dur * 0.7 - auto) / max(1, n))
            m["t"] = round(lt, 3)
            cues.append(["pop", round(start + lt, 3)])
            if m.get("kind") == "qr":
                cues.append(["scan", round(start + lt + 0.4, 3)])
    elif c == "diagram":
        steps = data.get("steps") or [[n.get("id")] for n in data.get("nodes", [])]
        ts = []
        for j, _ in enumerate(steps):
            lt = line_t(j)
            ts.append(round(lt if lt is not None else 0.3 + j * (dur - 0.6) / max(1, len(steps)), 3))
        data["step_t"] = ts
    elif c == "upi":
        # PIN dots fill during the second half unless stopped
        data.setdefault("pin_t", round(dur * 0.45, 3))


def fit_report(timeline: Dict[str, Any]) -> Dict[str, Any]:
    end = timeline["END"]
    hook_beat = timeline["beats"][0] if timeline["beats"] else None
    return {
        "duration": end,
        "in_target": TARGET[0] <= end <= TARGET[1],
        "hook_by_3s": bool(hook_beat and hook_beat["c"] == "hook" and hook_beat["start"] == 0.0),
        "speed_needed": round(end / TARGET[1], 3) if end > TARGET[1] else 1.0,
    }
