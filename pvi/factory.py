"""The factory CLI that GitHub Actions runs. It executes; Salesforce decides.

  python -m pvi.factory daily [--test]     fetch news -> Salesforce -> plan -> pump agents -> render if approved
  python -m pvi.factory pump               pump the agent flow until it waits for the factory or the owner
  python -m pvi.factory render             render the next approved episode, publish media, report back
  python -m pvi.factory post --platform Instagram|YouTube   guarded posting (OFF unless the owner turns it on)
"""
from __future__ import annotations

import argparse
import json
import os
import secrets
import shutil
import subprocess
import sys
import time
from pathlib import Path
from typing import Any, Dict, List

from . import ROOT, WORK, env, news, seo
from .sfapi import Salesforce

REPO = "pratiks2003/papa-vs-internet"
PAGES = "https://pratiks2003.github.io/papa-vs-internet"
CACHE = WORK / "cache"
WAITING = {"Approved", "Rendering", "Ready", "Held", "Rejected", "Posted", "Failed"}


def log(msg: str) -> None:
    print(time.strftime("%H:%M:%S"), msg, flush=True)


def pump(sf: Salesforce, timeout_s: int = 1500, until: set = WAITING) -> Dict[str, Any]:
    """Ask Salesforce to run agent steps and wait until the episode needs the factory or the owner."""
    t0 = time.time()
    last = None
    while time.time() - t0 < timeout_s:
        st = sf.get("status")
        if st.get("error"):
            return st
        if st.get("status") != last:
            log(f"episode: {st.get('status')} {st.get('decision') or ''} {st.get('reason') or ''}")
            last = st.get("status")
        if st.get("status") in until and not st.get("flow_running"):
            return st
        if not st.get("flow_running"):
            sf.post("tick")
        time.sleep(20)
    return sf.get("status")


def publish_media(files: Dict[str, Path], slug: str) -> Dict[str, str]:
    """Put files on the gh-pages branch (GitHub Pages) so the admin site and Instagram can play them.

    One squashed commit each time (old media pruned) keeps the repo small. Only the render workflow commits
    here (concurrency group), so there are no merge clashes.
    """
    token = env.get("GITHUB_TOKEN")
    tmp = WORK / "pages"
    if tmp.exists():
        shutil.rmtree(tmp)
    remote = f"https://x-access-token:{token}@github.com/{REPO}.git" if token else f"https://github.com/{REPO}.git"
    r = subprocess.run(["git", "clone", "--depth", "1", "--branch", "gh-pages", remote, str(tmp)], capture_output=True, text=True)
    if r.returncode != 0:
        tmp.mkdir(parents=True)
        subprocess.run(["git", "init", "-q", "-b", "gh-pages"], cwd=tmp, check=True)
        subprocess.run(["git", "remote", "add", "origin", remote], cwd=tmp, check=True)
    # site pages (privacy policy etc.) always mirror main/docs
    for f in (ROOT / "docs").glob("*.html"):
        shutil.copy(f, tmp / f.name)
    (tmp / ".nojekyll").touch()
    media = tmp / "media"
    media.mkdir(exist_ok=True)
    dirs = sorted([d for d in media.iterdir() if d.is_dir()], key=lambda d: d.stat().st_mtime)
    for d in dirs[:-40]:
        shutil.rmtree(d)
    dst = media / slug
    dst.mkdir(parents=True, exist_ok=True)
    urls = {}
    for name, src in files.items():
        shutil.copy(src, dst / name)
        urls[name] = f"{PAGES}/media/{slug}/{name}"
    git = lambda *a: subprocess.run(["git", *a], cwd=tmp, check=True, capture_output=True, text=True)
    git("config", "user.name", "pvi-factory")
    git("config", "user.email", "41898282+github-actions[bot]@users.noreply.github.com")
    git("checkout", "-q", "--orphan", "publish")
    git("add", "-A")
    git("commit", "-q", "-m", f"media {slug}")
    git("push", "-q", "-f", "origin", "publish:gh-pages")
    return urls


def render_next(sf: Salesforce) -> Dict[str, Any]:
    # render-only imports (numpy etc.) stay here so posting runs on a bare Python runner
    from .images import ImageClient
    from .ledger import Ledger
    from .produce import Options, produce
    job = sf.get("render/next")
    ep = job.get("episode")
    if not ep:
        log("nothing approved to render")
        return {"rendered": False}
    final = bool(job.get("final"))
    log(f"rendering {job.get('name')} ({'FINAL with Gemini voices' if final else 'preview with the free voice'}, "
        f"attempt {job.get('attempt')})")
    out = WORK / "episodes" / ep
    if out.exists():
        shutil.rmtree(out)
    led = Ledger(WORK / "ledger.json")
    try:
        led.seed(int(sf.get("ledger").get("neurons") or 0))
    except Exception as e:  # noqa: BLE001
        log(f"ledger sync failed: {e}")
    voices = {k: {"gemini": v.get("gemini"), "kokoro": v.get("kokoro"), "speed": v.get("speed") or 1.0,
                  "persona": v.get("persona") or ""} for k, v in (job.get("voices") or {}).items()}
    run_url = None
    if os.environ.get("GITHUB_RUN_ID"):
        run_url = f"https://github.com/{REPO}/actions/runs/{os.environ['GITHUB_RUN_ID']}"
    # Gemini is used only for the final render; previews use the free voice. Scenes and Gemini lines are cached
    # (actions/cache keeps work/cache between runs) so the final reuses the preview's pictures and retries are free.
    opts = Options(voice_engine="kokoro", final=final, scenes_dir=CACHE / "scenes" / ep, voice_cache=CACHE / "voices")
    def progress(text: str) -> None:
        try:
            sf.post("render/progress", {"episode": ep, "text": text, "run_url": run_url})
        except Exception:  # noqa: BLE001 - progress is nice to have, never a reason to fail
            pass
    progress("Starting " + ("the final reel" if final else "the preview reel"))
    try:
        res = produce(job["script"], out, opts, cast_voices=voices, image_client=ImageClient(led), log=log,
                      progress=progress)
    except Exception as e:  # noqa: BLE001 - infrastructure error: report, Salesforce decides
        sf.post("render/result", {"episode": ep, "ok": False, "stage": "render", "error": str(e)[:900], "run_url": run_url})
        raise
    finally:
        try:
            sf.post("ledger", {"neurons": led.spent()})
        except Exception:  # noqa: BLE001
            pass
    if not res.get("ok"):
        out.mkdir(parents=True, exist_ok=True)
        (out / "result.json").write_text(json.dumps(res, ensure_ascii=False, indent=1, default=str))
        sf.post("render/result", {"episode": ep, "ok": False, "stage": res.get("stage"), "issues": res.get("issues"),
                                  "run_url": run_url})
        log(f"script rejected at {res.get('stage')}: {res.get('issues')}")
        return {"rendered": False, "episode": ep}
    progress("Uploading the reel")
    slug = f"{ep}-{secrets.token_hex(4)}"
    urls = publish_media({"reel.mp4": Path(res["mp4"]), "cover.jpg": Path(res["cover"])}, slug)
    sc = job["script"]
    body = {"episode": ep, "ok": True, "video_url": urls["reel.mp4"], "cover_url": urls["cover.jpg"],
            "duration": res["duration"], "qa": res["qa"], "run_url": run_url,
            "ig_caption": seo.instagram(sc), "youtube": seo.youtube(sc), "final": final}
    body["qa"]["voice_notes"] = res.get("voice_notes")
    body["qa"]["scene_status"] = res.get("scene_status")
    body["qa"]["scene_substitutions"] = res.get("scene_substitutions")
    sf.post("render/result", body)
    log(f"rendered: {urls['reel.mp4']} ({res['duration']}s, craft_pass={res['qa']['craft_pass']})")
    return {"rendered": True, "episode": ep, "urls": urls}


def made_today(st: Dict[str, Any], today_ist: str) -> bool:
    """True if today's episode already exists and isn't dead (so a backup run should not make another)."""
    return st.get("created_ist") == today_ist and st.get("status") not in ("Failed", "Rejected", None)


def daily(sf: Salesforce, test: bool, if_needed: bool = False) -> None:
    if if_needed:
        today = time.strftime("%Y-%m-%d", time.gmtime(time.time() + 5.5 * 3600))
        st = sf.get("status")
        if made_today(st, today):
            log(f"today's episode already exists ({st.get('name')}: {st.get('status')}); continuing it instead")
            st = pump(sf)
            if st.get("status") == "Approved" and render_next(sf).get("rendered"):
                pump(sf, timeout_s=600)
            return
    sigs = news.fetch()
    log(f"news: {len(sigs)} signals")
    if sigs:
        log(f"salesforce: {sf.post('signals', {'signals': sigs})}")
    log(f"plan: {sf.post('plan', {'test': test})}")
    st = pump(sf)
    if st.get("status") in ("Approved",):
        r = render_next(sf)
        if r.get("rendered"):
            pump(sf, timeout_s=600)


def post(sf: Salesforce, platform: str, now: bool = False) -> None:
    """Guarded posting. Salesforce decides (the admin site's Posting switch, Pause, limits, owner approval):
    post/next returns an episode only when every check passes, and only in the posting window after the HQ post
    time (GitHub's timer can fire hours late). now=True is the owner's deliberate manual "post now"."""
    nxt = sf.get(f"post/next?platform={platform}" + ("&now=1" if now else ""))
    if not nxt.get("episode"):
        log(f"nothing to post: {nxt.get('reason')}")
        return
    from .publish import instagram, youtube
    try:
        if platform == "Instagram":
            r = instagram.publish(nxt["video_url"], nxt["ig_caption"] or "")
        else:
            r = youtube.publish(nxt["video_url"], nxt["yt_title"], nxt["yt_description"], nxt.get("yt_tags") or [])
        sf.post("post/result", {"episode": nxt["episode"], "platform": platform, "ok": True, **r})
        log(f"posted on {platform}: {r.get('permalink')}")
    except Exception as e:  # noqa: BLE001
        blocked = "API access blocked" in str(e)
        sf.post("post/result", {"episode": nxt["episode"], "platform": platform, "ok": False, "blocked": blocked,
                                "error": str(e)[:250]})
        log(f"post failed ({'BLOCKED: everything paused' if blocked else 'error'}): {e}")
        if blocked:
            sys.exit(0)   # stop immediately: no retries, no fallbacks
        raise


def main(argv: List[str] = None) -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", choices=["daily", "pump", "render", "post"])
    ap.add_argument("--test", action="store_true")
    ap.add_argument("--if-needed", action="store_true", help="scheduled runs: skip if today's episode exists")
    ap.add_argument("--platform", default="Instagram")
    ap.add_argument("--now", action="store_true", help="manual: post now instead of waiting for the HQ post time")
    a = ap.parse_args(argv)
    sf = Salesforce()
    if a.cmd == "daily":
        daily(sf, a.test, a.if_needed)
    elif a.cmd == "pump":
        st = pump(sf)
        if st.get("status") == "Approved":
            if render_next(sf).get("rendered"):
                pump(sf, timeout_s=600)
    elif a.cmd == "render":
        if render_next(sf).get("rendered"):
            pump(sf, timeout_s=600)
    else:
        post(sf, a.platform, a.now)


if __name__ == "__main__":
    main()
