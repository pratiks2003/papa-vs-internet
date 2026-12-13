"""Render a timeline to MP4 (silent) + cover JPG with Playwright (Chromium) and ffmpeg.

Folder layout made by prepare():  <dir>/index.html stage.css engine.js timeline.js fonts/ scenes/ stickers/
"""
from __future__ import annotations

import functools
import http.server
import json
import shutil
import socketserver
import subprocess
import threading
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional

from . import ASSETS, ROOT
from .cast import CAST

WEB = ROOT / "web"
FPS = 30
EMOTION_STICKER = {
    "shocked": "shocked", "worried": "shocked", "urgent": "shocked", "sad": "facepalm",
    "smug": "smug", "sarcastic": "smug", "sly": "smug", "calm": "smug",
    "angry": "angry", "laughing": "laughing", "happy": "laughing", "excited": "laughing",
    "proud": "proud", "thinking": "smug", "dramatic": "shocked", "neutral": None,
}
DEFAULT_EXPR = {"papa": "laughing", "mummy": "smug", "chintu": "proud", "bua": "laughing"}


def sticker_for(who: str, emotion: Optional[str]) -> Optional[str]:
    if who in ("scammer", "scammer_f"):
        return "emoji:😈"
    if who not in CAST:
        return None
    expr = EMOTION_STICKER.get(emotion or "neutral") or DEFAULT_EXPR[who]
    return f"stickers/{CAST[who].sticker(expr).name}"


def decorate(timeline: Dict[str, Any]) -> List[Path]:
    """Add sticker paths to lines/beats; return the sticker files the page needs."""
    need = set()
    for b in timeline["beats"]:
        for ln in b["lines"]:
            src = sticker_for(ln["who"], ln.get("emotion"))
            if src:
                ln["sticker_src"] = src
        st = b.get("sticker")
        if isinstance(st, dict) and st.get("who") in CAST:
            b["sticker_src"] = f"stickers/{CAST[st['who']].sticker(st.get('expr', 'shocked')).name}"
        if b["c"] == "explain_title":
            b["data"]["sticker_src"] = f"stickers/{CAST['chintu'].sticker('proud').name}"
        if b["c"] == "chat" and b["data"].get("avatar_who") in CAST:
            b["data"]["avatar_src"] = f"stickers/{CAST[b['data']['avatar_who']].sticker('laughing').name}"
    for b in timeline["beats"]:
        for src in [b.get("sticker_src"), b["data"].get("sticker_src"), b["data"].get("avatar_src")] + \
                   [ln.get("sticker_src") for ln in b["lines"]]:
            if src and src.startswith("stickers/"):
                need.add(ASSETS / "characters" / src)
    return sorted(need)


def placeholder_scene(path: Path, label: str) -> None:
    from PIL import Image, ImageDraw
    im = Image.new("RGB", (896, 1600), (60, 50, 80))
    d = ImageDraw.Draw(im)
    for y in range(0, 1600, 8):
        d.rectangle((0, y, 896, y + 8), fill=(70 + y // 20, 50 + y // 40, 90))
    d.text((60, 760), f"SCENE {label}", fill=(255, 255, 255))
    path.parent.mkdir(parents=True, exist_ok=True)
    im.save(path)


def prepare(timeline: Dict[str, Any], out_dir: Path, scenes_dir: Optional[Path] = None) -> Path:
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    for f in ("index.html", "stage.css", "engine.js"):
        shutil.copy(WEB / f, out / f)
    (out / "fonts").mkdir(exist_ok=True)
    for f in (ASSETS / "fonts").glob("*"):
        if f.suffix in (".ttf", ".woff2"):
            shutil.copy(f, out / "fonts" / f.name)
    (out / "stickers").mkdir(exist_ok=True)
    for p in decorate(timeline):
        shutil.copy(p, out / "stickers" / p.name)
    (out / "scenes").mkdir(exist_ok=True)
    for b in timeline["beats"]:
        sid = b.get("scene")
        if not sid:
            continue
        dst = out / "scenes" / f"{sid}.png"
        src = (Path(scenes_dir) / f"{sid}.png") if scenes_dir else None
        if src and src.exists():
            shutil.copy(src, dst)
        elif not dst.exists():
            placeholder_scene(dst, sid)
    (out / "timeline.js").write_text("window.TIMELINE = " + json.dumps(timeline, ensure_ascii=False) + ";\n",
                                     encoding="utf-8")
    return out


class _Server:
    def __init__(self, directory: Path):
        h = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(directory))
        h.log_message = lambda *a: None
        self.srv = socketserver.TCPServer(("127.0.0.1", 0), h)
        self.port = self.srv.server_address[1]
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()

    def close(self):
        self.srv.shutdown()
        self.srv.server_close()


OVERFLOW_JS = """() => {
  // layout boxes (offset*), so slide-in/pop animations (transforms) don't count as overflow
  const box = e => { let x = 0, y = 0, n = e; while (n) { x += n.offsetLeft; y += n.offsetTop; n = n.offsetParent; }
    return {l: x, t: y, r: x + e.offsetWidth, b: y + e.offsetHeight}; };
  const bad = [];
  for (const e of document.querySelectorAll('.msg,.c,.hooktxt,.node .t,.pt,.note,#cap .t,.brandhdr,.sheet .amt,.cmp .t,.sub,.urlbar .u')) {
    if (!e.offsetParent) continue;
    const r = box(e);
    if (r.r > 1080 + 2 || r.l < -2 || r.b > 1920 + 2) bad.push(e.className + ':' + (e.textContent||'').slice(0,40));
    if (e.scrollWidth > e.clientWidth + 4 && getComputedStyle(e).overflow !== 'visible') bad.push('clip ' + e.className);
  }
  return bad;
}"""


def render(page_dir: Path, mp4: Optional[Path] = None, stills: Iterable[float] = (), cover: Optional[Path] = None,
           cover_t: float = 1.1, check_every: float = 0.5) -> Dict[str, Any]:
    """Render frames. Returns {END, overflow: [...], errors: [...]}"""
    from playwright.sync_api import sync_playwright
    page_dir = Path(page_dir)
    srv = _Server(page_dir)
    errors: List[str] = []
    overflow: List[str] = []
    try:
        with sync_playwright() as p:
            br = p.chromium.launch()
            pg = br.new_page(viewport={"width": 1080, "height": 1920})
            pg.on("pageerror", lambda e: errors.append(str(e)))
            pg.goto(f"http://127.0.0.1:{srv.port}/index.html")
            pg.wait_for_function("window.ready === true", timeout=60_000)
            end = pg.evaluate("END")
            for t in stills:
                pg.evaluate(f"renderAt({t})")
                pg.screenshot(path=str(page_dir / f"still_{t:05.2f}.png"))
            if cover:
                pg.evaluate(f"renderAt({cover_t})")
                pg.screenshot(path=str(cover), type="jpeg", quality=90)
            if mp4:
                ff = subprocess.Popen(["ffmpeg", "-y", "-loglevel", "error", "-f", "image2pipe", "-framerate", str(FPS),
                                       "-i", "-", "-c:v", "libx264", "-preset", "medium", "-pix_fmt", "yuv420p",
                                       "-crf", "20", str(mp4)], stdin=subprocess.PIPE)
                step = max(1, int(check_every * FPS))
                for k in range(int(end * FPS)):
                    pg.evaluate(f"renderAt({k / FPS})")
                    if k % step == 0:
                        for o in pg.evaluate(OVERFLOW_JS):
                            if o not in overflow:
                                overflow.append(o)
                    ff.stdin.write(pg.screenshot(type="jpeg", quality=92))
                ff.stdin.close()
                if ff.wait() != 0:
                    errors.append("ffmpeg failed")
            br.close()
    finally:
        srv.close()
    return {"END": end, "overflow": overflow, "errors": errors}
