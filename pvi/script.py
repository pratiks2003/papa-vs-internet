"""Episode script format (what the Salesforce Writer agent returns) and its validator.

The writer never writes HTML. It picks components and fills them with data:

{
  "kind": "scam" | "explainer",
  "topic": "OLX QR code scam",            "tech": "QR codes",
  "hook": "PAPA ALMOST LOST ₹8,000 😱",
  "scenes": [ {"id": "s1", "characters": ["papa"], "action": "{papa} on a sofa grinning at his phone"} ],
  "beats": [
     {"c": "hook",  "scene": "s1", "lines": [{"who": "narrator", "text": "...", "emotion": "dramatic"}]},
     {"c": "chat",  "data": {...}, "lines": [...], "fx": ["stop@2", "circle@2"]},
     ...
  ],
  "news": {"date": "2026-12-12", "source": "Mumbai Police", "line": "...", "url": "https://..."},
  "seo": {"title": "...", "caption": "...", "hashtags": ["#..."], "keywords": ["..."]}
}

Every line is voiced. A beat lasts as long as its lines (plus small padding), or `hold` seconds if it has none.
"""
from __future__ import annotations

import re
from typing import Any, Dict, List

SPEAKERS = {"papa", "mummy", "chintu", "bua", "narrator", "scammer", "scammer_f"}
EMOTIONS = {"neutral", "excited", "shocked", "smug", "angry", "worried", "proud", "dramatic", "calm", "happy",
            "sad", "sly", "urgent", "sarcastic", "laughing", "thinking"}
FX = {"punch", "shake", "red", "stop", "circle", "flash", "zoom"}

# component -> required data keys
COMPONENTS: Dict[str, tuple] = {
    "hook": (),                      # uses beat.scene + script.hook
    "scene": (),                     # uses beat.scene
    "chat": ("title", "messages"),
    "sms": ("messages",),
    "call": ("caller",),
    "upi": ("payee", "amount"),
    "website": ("url", "title"),
    "email": ("sender", "subject", "body"),
    "notifications": ("items",),
    "split": ("phone", "laptop"),
    "diagram": ("nodes",),
    "explain_title": (),
    "explain": ("compare",),
    "news": (),                      # uses script.news
    "tip": ("rule",),
}
SCENE_COMPONENTS = {"hook", "scene"}
MAX_SCENES = 6
FX_RE = re.compile(r"^([a-z]+)(?:@(\d+|end))?$")


def _err(errors: List[str], msg: str) -> None:
    errors.append(msg)


def validate(s: Dict[str, Any]) -> List[str]:
    """Return a list of problems (empty = valid). Never raises on bad input."""
    e: List[str] = []
    if not isinstance(s, dict):
        return ["script is not an object"]
    if s.get("kind") not in ("scam", "explainer"):
        _err(e, "kind must be 'scam' or 'explainer'")
    hook = s.get("hook")
    if not isinstance(hook, str) or not hook.strip():
        _err(e, "hook text missing")
    elif len(hook) > 48:
        _err(e, f"hook too long ({len(hook)} chars, max 48): a stranger must get it in 1 second")
    scenes = s.get("scenes") or []
    if not isinstance(scenes, list):
        _err(e, "scenes must be a list")
        scenes = []
    if len(scenes) > MAX_SCENES:
        _err(e, f"too many scenes ({len(scenes)}, max {MAX_SCENES})")
    scene_ids = set()
    for sc in scenes:
        if not isinstance(sc, dict) or not sc.get("id") or not sc.get("action"):
            _err(e, "each scene needs id and action")
            continue
        scene_ids.add(sc["id"])
        chars = sc.get("characters") or []
        bad = [c for c in chars if c not in ("papa", "mummy", "chintu", "bua")]
        if bad:
            _err(e, f"scene {sc['id']}: unknown characters {bad}")
        if not 1 <= len(chars) <= 3:
            _err(e, f"scene {sc['id']}: 1-3 characters per scene")
        for c in chars:
            if "{" + c + "}" not in sc["action"]:
                _err(e, f"scene {sc['id']}: action must mention {{{c}}}")
        if len(sc["action"]) > 220:
            _err(e, f"scene {sc['id']}: action too long (keep image prompts short)")
    beats = s.get("beats") or []
    if not isinstance(beats, list) or len(beats) < 5:
        _err(e, "need at least 5 beats")
        beats = beats if isinstance(beats, list) else []
    kinds = []
    for i, b in enumerate(beats):
        if not isinstance(b, dict):
            _err(e, f"beat {i}: not an object")
            continue
        c = b.get("c")
        kinds.append(c)
        if c not in COMPONENTS:
            _err(e, f"beat {i}: unknown component {c!r}")
            continue
        data = b.get("data") or {}
        for k in COMPONENTS[c]:
            if k not in data:
                _err(e, f"beat {i} ({c}): data.{k} missing")
        if c in SCENE_COMPONENTS and b.get("scene") not in scene_ids:
            _err(e, f"beat {i} ({c}): scene {b.get('scene')!r} not defined")
        lines = b.get("lines") or []
        if not lines and not b.get("hold"):
            _err(e, f"beat {i} ({c}): needs lines or hold seconds")
        for j, ln in enumerate(lines):
            if not isinstance(ln, dict) or not str(ln.get("text", "")).strip():
                _err(e, f"beat {i} line {j}: text missing")
                continue
            if ln.get("who") not in SPEAKERS:
                _err(e, f"beat {i} line {j}: unknown speaker {ln.get('who')!r}")
            if len(ln["text"]) > 160:
                _err(e, f"beat {i} line {j}: line too long (max 160 chars)")
            if ln.get("emotion") and ln["emotion"] not in EMOTIONS:
                _err(e, f"beat {i} line {j}: unknown emotion {ln['emotion']!r}")
        for f in b.get("fx") or []:
            m = FX_RE.match(str(f))
            if not m or m.group(1) not in FX:
                _err(e, f"beat {i}: bad fx {f!r}")
            elif m.group(2) not in (None, "end") and int(m.group(2)) >= max(1, len(lines)):
                _err(e, f"beat {i}: fx {f!r} points past the last line")
        if c == "chat":
            for j, m in enumerate(data.get("messages") or []):
                at = m.get("at")
                if at is not None and (not isinstance(at, int) or at >= max(1, len(lines))):
                    _err(e, f"beat {i}: message {j} 'at' must be a line index < {len(lines)}")
    if kinds and kinds[0] != "hook":
        _err(e, "first beat must be the hook")
    if s.get("kind") == "scam":
        for need in ("news", "tip"):
            if need not in kinds:
                _err(e, f"scam episode needs a {need} beat")
        if "stop" not in " ".join(" ".join(b.get("fx") or []) for b in beats if isinstance(b, dict)):
            _err(e, "scam episode needs the STOP freeze (fx stop@k)")
    if "explain" not in kinds:
        _err(e, "needs an 'Explain Like I'm Papa' beat (c: explain)")
    news = s.get("news")
    if "news" in kinds:
        if not isinstance(news, dict) or not all(news.get(k) for k in ("date", "source", "line", "url")):
            _err(e, "news needs date, source, line and url")
        elif not re.match(r"^\d{4}-\d{2}-\d{2}$", str(news["date"])):
            _err(e, "news.date must be YYYY-MM-DD")
        elif not str(news["url"]).startswith("https://"):
            _err(e, "news.url must be https")
    seo = s.get("seo")
    if not isinstance(seo, dict) or not seo.get("title") or not seo.get("caption"):
        _err(e, "seo needs title and caption")
    return e


def all_lines(s: Dict[str, Any]) -> List[Dict[str, Any]]:
    return [ln for b in s.get("beats", []) for ln in (b.get("lines") or [])]


def word_count(s: Dict[str, Any]) -> int:
    return sum(len(str(ln.get("text", "")).split()) for ln in all_lines(s))
